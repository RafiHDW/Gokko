import 'package:flutter/foundation.dart';

import '../../../core/models/character.dart';
import '../../../core/models/gallery_entry.dart';
import '../../../core/models/persona.dart';
import '../sync_models.dart';
import '../sync_repo_interfaces.dart';
import 'sync_binary_asset_syncer.dart';
import 'sync_gallery_merge.dart';
import 'sync_image_hashes.dart';
import 'sync_merged_parts.dart';
import 'sync_queue.dart';

/// Applies pulled characters and personas together with their pictures.
///
/// The pictures are fetched before anything is stored, so a failed download
/// leaves the entry as it was and the next pull tries again.
class SyncProfilePuller {
  final SyncCharacterStore _characters;
  final SyncPersonaStore _personas;
  final SyncBinaryAssetSyncer _binaries;
  final SyncMergedParts _merged;
  final SyncImageHashes _hashes;

  /// Characters whose avatar this pull already looked for.
  final Map<String, Future<void>> _avatarLookups = {};

  /// Characters this pull applies themselves.
  Set<String> _applying = const {};

  SyncProfilePuller(
    this._characters,
    this._personas,
    this._binaries,
    this._merged,
    SyncImageStore images,
  ) : _hashes = SyncImageHashes(images);

  void beginPull(Iterable<SyncManifestEntry> entries) {
    _avatarLookups.clear();
    _applying = {
      for (final e in entries)
        if (e.type == 'character' && !e.deleted) e.id,
    };
  }

  /// Returns the [entry] to record, and whether this device kept something of
  /// its own that the next push must send.
  Future<({SyncManifestEntry entry, bool kept})> pullCharacter(
    SyncManifestEntry entry,
    Map<String, dynamic> cloud,
  ) async {
    final id = entry.id;
    final json = Map<String, dynamic>.from(cloud)
      ..remove('avatarPath')
      ..remove('gallery')
      ..remove(galleryRemovedKey);
    final character = Character.fromJson(json);
    final local = await _characters.getById(id);
    final avatar = await _fetchAvatar(
      entry,
      here: local?.avatarPath,
      there: cloud['avatarPath'],
      cloudPathFor: (ext) => galleryCloudPath(id, 'avatar', ext),
    );
    final arrived = await _fetchImages(
      id,
      _merged.wantedImages(id, cloud, local?.gallery ?? const []),
    );
    final saved = avatar.image == null
        ? null
        : await _binaries.saveAvatar(id, avatar.image!);
    // The user may have changed the pictures while these were loading.
    final latest = await _characters.getById(id);
    final gallery = _merged.foldGallery(
      entry,
      cloud,
      local: latest?.gallery ?? const [],
      arrived: arrived,
    );
    await _characters.put(
      character.copyWith(
        avatarPath: saved ?? await _existing(latest?.avatarPath),
        gallery: gallery.gallery,
      ),
    );
    await _deleteFiles(gallery.dropped);
    return (entry: avatar.entry, kept: avatar.kept);
  }

  Future<({SyncManifestEntry entry, bool kept})> pullPersona(
    SyncManifestEntry entry,
    Map<String, dynamic> cloud,
  ) async {
    final id = entry.id;
    final persona = Persona.fromJson({...cloud}..remove('avatarPath'));
    final avatar = await _fetchAvatar(
      entry,
      here: (await _personas.getById(id))?.avatarPath,
      there: cloud['avatarPath'],
      cloudPathFor: (ext) => personaAvatarCloudPath(id, ext),
    );
    final saved = avatar.image == null
        ? null
        : await _binaries.saveAvatar(id, avatar.image!);
    final latest = await _personas.getById(id);
    await _personas.put(
      persona.copyWith(avatarPath: saved ?? latest?.avatarPath),
    );
    return (entry: avatar.entry, kept: avatar.kept);
  }

  /// Folds only the gallery of a character file in.
  Future<void> foldGallery(
    SyncManifestEntry entry,
    Map<String, dynamic> cloud,
  ) async {
    final id = entry.id;
    final local = await _characters.getById(id);
    if (local == null) return;
    final arrived = await _fetchImages(
      id,
      _merged.wantedImages(id, cloud, local.gallery),
    );
    final latest = await _characters.getById(id);
    if (latest == null) return;
    final result = _merged.foldGallery(
      entry,
      cloud,
      local: latest.gallery,
      arrived: arrived,
    );
    if (!listEquals(result.gallery, latest.gallery)) {
      await _characters.put(latest.copyWith(gallery: result.gallery));
    }
    await _deleteFiles(result.dropped);
  }

  /// Looks once more for images whose file was not in the cloud. They are
  /// extras by now, so a failure only means waiting for the next pull.
  Future<void> retryMissingImages() async {
    for (final id in _merged.charactersMissingImages.toList()) {
      final images = _merged.missingImages(id).values.toList();
      final Map<String, GalleryEntry> arrived;
      try {
        arrived = await _fetchImages(id, images);
      } catch (e) {
        debugPrint('[sync] missing images of $id: ${e.runtimeType}');
        continue;
      }
      final latest = arrived.isEmpty ? null : await _characters.getById(id);
      if (latest == null) continue;
      await _characters.put(
        latest.copyWith(gallery: [...latest.gallery, ...arrived.values]),
      );
      for (final image in arrived.values) {
        _merged.arrivedLate(id, image);
      }
    }
  }

  /// A pulled chat needs a picture for its character. A local one is never
  /// replaced: that is up to the character's own entry.
  Future<void> ensureAvatar(String charId) => _applying.contains(charId)
      ? Future.value()
      : _avatarLookups[charId] ??= _lookUpAvatar(charId);

  Future<void> _lookUpAvatar(String charId) async {
    final local = await _characters.getById(charId);
    if (local == null || await _binaries.hasFile(local.avatarPath)) return;
    try {
      final image = await _binaries.download(
        (ext) => galleryCloudPath(charId, 'avatar', ext),
        local.avatarPath,
      );
      if (image == null) return;
      final latest = await _characters.getById(charId);
      if (latest == null || await _binaries.hasFile(latest.avatarPath)) return;
      final path = await _binaries.saveAvatar(charId, image);
      await _characters.put(latest.copyWith(avatarPath: path));
    } catch (e) {
      // The chat itself arrived.
      debugPrint('[sync] avatar of $charId: ${e.runtimeType}');
    }
  }

  /// The avatar to store for [entry], or none when the one [here] stays.
  Future<({CloudImage? image, SyncManifestEntry entry, bool kept})>
  _fetchAvatar(
    SyncManifestEntry entry, {
    required String? here,
    required Object? there,
    required String Function(String ext) cloudPathFor,
  }) async {
    final hasLocal = await _binaries.hasFile(here);
    final localHash = hasLocal ? await _hashes.of(here) : '';
    final storedThere = there is String && there.isNotEmpty ? there : null;
    // What was recorded says which picture the entry means.
    final same = hasLocal && entry.detail == localHash;
    final none = storedThere == null && (entry.detail ?? '').isEmpty;
    final image = same || none
        ? null
        : await _binaries.download(cloudPathFor, storedThere);
    if (entry.detail != null) return (image: image, entry: entry, kept: false);

    // An older version wrote it, without saying which picture it has.
    final cloudHash = image == null ? '' : SyncImageHashes.ofBytes(image.bytes);
    final described = entry.withParts(detail: cloudHash, merged: entry.merged);
    // It compares pictures by size only, so one of the same size as the one
    // here is not a change made there: that device never noticed the new one.
    final stale =
        image != null &&
        hasLocal &&
        cloudHash != localHash &&
        await _binaries.sizeOf(here) == image.bytes.length;
    return (image: stale ? null : image, entry: described, kept: stale);
  }

  /// Every image that is in the cloud, stored here. Throws once all were tried
  /// when one failed.
  Future<Map<String, GalleryEntry>> _fetchImages(
    String charId,
    List<GalleryEntry> images,
  ) async {
    final arrived = <String, GalleryEntry>{};
    final errors = <Object>[];
    for (final e in images) {
      try {
        final image = await _binaries.download(
          (ext) => galleryCloudPath(charId, e.id, ext),
          e.imagePath,
        );
        if (image == null) continue;
        arrived[e.id] = e.copyWith(
          characterId: charId,
          imagePath: await _binaries.saveGalleryImage(charId, e.id, image),
        );
      } catch (error) {
        errors.add(error);
      }
    }
    if (errors.isNotEmpty) throw SyncQueueAggregateError(errors);
    return arrived;
  }

  Future<String?> _existing(String? path) async =>
      await _binaries.hasFile(path) ? path : null;

  Future<void> _deleteFiles(List<GalleryEntry> images) async {
    for (final image in images) {
      await _binaries.deleteFile(image.imagePath);
    }
  }
}

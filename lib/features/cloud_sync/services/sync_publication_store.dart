import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../cloud_adapter.dart';
import '../cloud_versions.dart';
import '../sync_models.dart';
import 'sync_manifest_parts.dart';
import 'sync_publication.dart';
import 'sync_serialization.dart';

/// Reads the manifest together with pending writes and tracks retry ownership.
class SyncPublicationStore {
  static const _ownPublicationKey = 'gz_sync_own_publication_paths';
  final CloudAdapter _adapter;

  SyncPublicationStore(this._adapter);

  /// The version of the manifest [read] last found, taken before the file
  /// itself: if it is off, it is too old, never too new.
  String? listedVersion;

  Future<String> announce(
    String deviceId,
    Set<String> earlier,
    Map<String, SyncPublicationChange> changes,
  ) async {
    final createdAt = DateTime.now().millisecondsSinceEpoch;
    final path = SyncPublication.pathFor(deviceId, createdAt);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_ownPublicationKey, [...earlier, path]);
    final notice = SyncPublication(
      deviceId: deviceId,
      createdAt: createdAt,
      changes: changes,
    );
    await _adapter.upload(path, jsonEncode(notice.toJson()));
    return path;
  }

  /// Reads the notices of pushes that stopped before their manifest and
  /// applies the verified ones to the listed manifest. Costs one listing per sync, and
  /// while notices exist, one download per notice and per announced file.
  ///
  /// A failed listing allows only a no-op push. Pulls must also verify
  /// notices before applying files or accepting a cloud version as a base.
  Future<SyncPublicationView> read({
    bool allowIncompleteListing = false,
  }) async {
    SyncManifest? listed;
    final manifestPath = cloudPath('manifest', 'manifest');
    try {
      listedVersion = await cloudVersionsOf(_adapter)?.versionOf(manifestPath);
      final raw = await _adapter.download(manifestPath);
      final json = jsonDecode(raw) as Map<String, dynamic>;
      if (json['entries'] is! Map) throw const FormatException();
      listed = await SyncManifestParts.attach(
        _adapter,
        SyncManifest.fromJson(json),
      );
    } on CloudFileNotFoundException {
      // A first push can leave notices before creating its manifest.
    } catch (_) {
      throw const SyncPublicationUnknownException.manifest();
    }

    // Older libraries have no pending folder. Dropbox reports a generic
    // listing error for a missing directory, including on a first pull.
    try {
      await _adapter.ensureFolder(SyncPublication.folder);
    } catch (_) {
      throw const SyncPublicationUnknownException();
    }
    List<CloudFileInfo> files;
    try {
      files = await _adapter.listFolder(SyncPublication.folder);
    } on CloudFileNotFoundException {
      files = const [];
    } catch (_) {
      if (!allowIncompleteListing) {
        throw const SyncPublicationUnknownException();
      }
      return SyncPublicationView(listed, const {}, const {}, false);
    }
    final notices = <String, SyncPublication>{};
    for (final file in files) {
      if (file.isFolder || !file.name.endsWith('.json')) continue;
      final path = '${SyncPublication.folder}/${file.name}';
      try {
        final notice = SyncPublication.tryParse(
          jsonDecode(await _adapter.download(path)),
        );
        if (notice == null) throw const FormatException();
        notices[path] = notice;
      } catch (_) {
        // Even a vanished notice could mean the listed manifest is stale.
        // Provider errors and FormatException may contain sensitive bytes.
        throw const SyncPublicationUnknownException.damaged();
      }
    }
    late ({bool hasKeys, String hash}) apiPayload;
    return SyncPublicationView.reconcile(listed, notices, (path) async {
      try {
        final decoded =
            jsonDecode(await _adapter.download(path)) as Map<String, dynamic>;
        if (path == cloudPath('api_presets', 'api_presets')) {
          final items = decoded['items'] as List;
          apiPayload = (
            hash: SyncSerialization.computeSyncHash(items),
            hasKeys: items.any(
              (item) =>
                  (item['apiKey'] as String?)?.isNotEmpty == true ||
                  (item['embeddingApiKey'] as String?)?.isNotEmpty == true,
            ),
          );
        }
        return SyncPublication.fingerprint(decoded);
      } on CloudFileNotFoundException {
        return null;
      } catch (_) {
        throw const SyncPublicationUnknownException.damaged();
      }
    }, apiPayload: () => apiPayload);
  }

  Future<Set<String>> ownNotices(
    SyncPublicationView view,
    String deviceId,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    return {
      for (final path
          in prefs.getStringList(_ownPublicationKey) ?? const <String>[])
        if (view.notices[path]?.deviceId == deviceId) path,
    };
  }

  /// Entries this device's own stopped push placed in the cloud are
  /// versions it holds: they become its base, so its retry publishes them
  /// (or its later edits upload over them) instead of asking about itself.
  ///
  /// Match the exact paths recorded before upload across repeated failures.
  Future<SyncManifest> withOwnPublishedBases(
    SyncManifest previous,
    SyncPublicationView publications,
    String deviceId,
  ) async {
    final cloud = publications.manifest;
    if (cloud == null || publications.promotedBy.isEmpty) return previous;
    final owned = await ownNotices(publications, deviceId);
    final own = [
      for (final p in publications.promotedBy.entries)
        if (owned.contains(p.value)) p.key,
    ];
    if (own.isEmpty) return previous;
    return previous.copyWith(
      entries: {
        ...previous.entries,
        for (final key in own)
          if (cloud.entries[key] != null) key: cloud.entries[key]!,
      },
    );
  }

  /// After this push's manifest is published: removes the notice it wrote
  /// ([written]), earlier pushes recorded locally and abandoned notices.
  /// The published manifest lists every verified change they announced, so
  /// they protect nothing more. Younger ones may belong to a push still
  /// uploading. Failures are left for the next push.
  Future<void> removeSettled(
    SyncPublicationView publications, {
    required String? written,
    required Set<String> earlier,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final paths = <String>{
      ?written,
      for (final n in publications.notices.entries)
        if (earlier.contains(n.key) ||
            now - n.value.createdAt >
                SyncPublication.abandonAfter.inMilliseconds)
          n.key,
    };
    for (final path in paths) {
      try {
        await _adapter.deleteFile(path);
      } catch (_) {
        debugPrint('[sync] pending notice cleanup failed');
      }
    }
    // Published: nothing of this device's is unlisted any more.
    await (await SharedPreferences.getInstance()).remove(_ownPublicationKey);
  }
}

/// Sync stopped before accepting unverified cloud data.
class SyncPublicationUnknownException implements Exception {
  final String _message;

  const SyncPublicationUnknownException()
    : _message =
          'Cannot list pending cloud syncs. Check your connection and retry.';

  const SyncPublicationUnknownException.manifest()
    : _message =
          'Cannot read the cloud sync manifest. Retry after checking your connection and cloud backup.';

  const SyncPublicationUnknownException.damaged()
    : _message =
          'Cannot verify a pending cloud sync. Retry with an updated app. '
          'If this persists, back up the cloud folder and restore the damaged '
          'pending notice or its data file from provider version history before syncing.';

  @override
  String toString() => _message;
}

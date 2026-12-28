import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../cloud_adapter.dart';
import '../sync_models.dart';
import '../sync_repo_interfaces.dart';
import 'sync_serialization.dart';

/// The hashes version 18 added ([SyncManifestEntry.detail] and
/// [SyncManifestEntry.merged]), in a cloud file next to the manifest.
///
/// The manifest carries them too, and there they count: the two files are
/// written one after the other, and another device can come in between. This
/// file is for entries whose hashes the manifest lost. A version before 18
/// rewrites the whole manifest without fields it does not know, but never
/// touches a file it does not know. Each record names the
/// [SyncManifestEntry.hash] it belongs to: once an older version uploads
/// something else for the entry, the record no longer applies and the entry
/// reads as written by an older version.
abstract final class SyncManifestParts {
  static final _path = cloudPath(manifestPartsType, manifestPartsType);

  static Future<SyncManifest> attach(
    CloudAdapter adapter,
    SyncManifest manifest,
  ) async {
    final Object? parts;
    try {
      parts = (jsonDecode(await adapter.download(_path)) as Map)['parts'];
    } on CloudFileNotFoundException {
      return manifest;
    } on FormatException {
      // Nothing is lost: entries read as an older version's, and the next
      // push writes the file again.
      debugPrint('[sync] manifest parts are not readable');
      return manifest;
    }
    if (parts is! Map) return manifest;
    return manifest.copyWith(
      entries: {
        for (final e in manifest.entries.entries)
          e.key: switch (parts[e.key]) {
            {'hash': final String hash} && final Map<dynamic, dynamic> part
                when hash == e.value.hash &&
                    !e.value.deleted &&
                    e.value.detail == null &&
                    e.value.merged == null =>
              e.value.withParts(
                detail: part['detail'] as String?,
                merged: part['merged'] as String?,
              ),
            _ => e.value,
          },
      },
    );
  }

  static Future<void> upload(
    CloudAdapter adapter,
    Iterable<SyncManifestEntry> entries,
  ) => adapter.upload(
    _path,
    jsonEncode({
      'version': SyncManifest.currentVersion,
      'parts': {
        for (final e in entries)
          if (!e.deleted && (e.detail != null || e.merged != null))
            e.key: {'hash': e.hash, 'detail': ?e.detail, 'merged': ?e.merged},
      },
    }),
  );
}

/// Fills in [SyncManifestEntry.detail] where a version before 18 left it out,
/// so that updating a synced device, or sharing a folder with one that is not
/// updated, does not look like an edit of everything.
class SyncPartsUpgrade {
  static const _parallel = 4;

  final CloudAdapter _adapter;
  final SyncMemoryBookStore _memoryBooks;

  SyncPartsUpgrade(this._adapter, this._memoryBooks);

  /// [base] and [cloud] with the details they lack.
  Future<({SyncManifest base, SyncManifest? cloud})> align({
    required SyncManifest local,
    required SyncManifest base,
    required SyncManifest? cloud,
  }) async {
    if (cloud == null) return (base: base, cloud: null);
    final bases = {...base.entries};
    final clouds = {...cloud.entries};
    final asked = <Future<void> Function()>[];
    for (final key in {...bases.keys, ...clouds.keys}) {
      final l = local.entries[key];
      final b = bases[key];
      final c = clouds[key];
      final here = l == null || l.deleted ? null : l.detail;
      void settle(String? baseDetail, String? cloudDetail) {
        if (b != null && baseDetail != null) {
          bases[key] = b.withParts(detail: baseDetail, merged: b.merged);
        }
        if (c != null && cloudDetail != null) {
          clouds[key] = c.withParts(detail: cloudDetail, merged: c.merged);
        }
      }

      final cloudLive = c != null && !c.deleted;
      if (b == null || b.deleted) {
        // The same content on both sides, never synced here.
        if (here != null &&
            cloudLive &&
            c.detail == null &&
            c.hash == l!.hash) {
          settle(null, here);
        }
        continue;
      }
      final cloudUnmoved = cloudLive && c.hash == b.hash;
      if (b.detail != null) {
        if (cloudUnmoved && c.detail == null) settle(null, b.detail);
        continue;
      }
      // First sync since the update.
      if (here == null) {
        if (cloudUnmoved && c.detail != null) settle(c.detail, null);
        continue;
      }
      final localUnmoved = l!.hash == b.hash;
      if (l.type == 'memory_book' &&
          localUnmoved &&
          cloudUnmoved &&
          here != (c.detail ?? '')) {
        asked.add(() async {
          final agreed = await _agreedMemorySettings(c, here);
          settle(agreed.base, agreed.cloud);
        });
        continue;
      }
      if (!localUnmoved && cloudUnmoved && l.type != 'memory_book') {
        settle(c.detail, null);
        continue;
      }
      settle(here, cloudUnmoved ? c.detail ?? here : null);
    }
    for (var i = 0; i < asked.length; i += _parallel) {
      await Future.wait([
        for (final ask in asked.skip(i).take(_parallel)) ask(),
      ]);
    }
    return (
      base: base.copyWith(entries: bases),
      cloud: cloud.copyWith(entries: clouds),
    );
  }

  /// The settings both sides last agreed on, for a memory book whose entries
  /// are the same here and in the cloud. Older versions uploaded the settings
  /// without comparing them, so the file has the ones of the last upload.
  ///
  /// Once an updated device uploaded its settings, the file no longer tells
  /// what they were before. Then the newer book counts as the changed one:
  /// only its settings differ, and asking about every book would be worse.
  Future<({String base, String cloud})> _agreedMemorySettings(
    SyncManifestEntry cloud,
    String here,
  ) async {
    final Map<String, dynamic> data;
    try {
      data = await SyncSerialization.readRequiredCloudEntity(_adapter, cloud);
    } on CloudFileNotFoundException {
      return (base: here, cloud: here);
    }
    final there = SyncSerialization.memorySettingsHash(data['settings']);
    final listed = cloud.detail;
    if (listed == null || there == here) return (base: there, cloud: there);
    final book = await _memoryBooks.getBySessionId(cloud.id);
    final updatedAt = data['updatedAt'];
    final newerHere =
        book != null && updatedAt is int && book.updatedAt > updatedAt;
    return (base: newerHere ? listed : here, cloud: listed);
  }
}

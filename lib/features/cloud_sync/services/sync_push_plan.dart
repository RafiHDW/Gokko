import '../sync_models.dart';
import 'sync_conflict.dart';

/// Three-way sync decisions for one manifest entry.
///
/// The base is the entry this device last agreed on with the cloud: its
/// previous manifest entry. It is written only when a push uploaded the entry
/// or found it equal, or when a pull applied or accepted it, so "local
/// changed" and "cloud changed" are both measured against a version both
/// sides really held. Timestamps decide nothing while a base exists.
///
/// The local entry must already have `acceptedLocalHashes` applied (the
/// manifest builder does this), so a payload that only re-encoded on pull
/// does not count as a local edit.
///
/// Merge-only types (usage statistics, theme folders) and reconciliation
/// state never come here: the engine folds the cloud copy in before the
/// manifest is built and keeps its own rules for them.
abstract final class SyncPushPlan {
  /// What a push does with a live local entry.
  static SyncPushAction push({
    required SyncManifestEntry local,
    required SyncManifestEntry? cloud,
    required SyncManifestEntry? base,
  }) {
    if (cloud == null) return SyncPushAction.upload;
    if (cloud.deleted) {
      // A restore must follow acceptance of this particular deletion.
      if (base == null) return SyncPushAction.skipNoBase;
      if (base.deleted && base.updatedAt == cloud.updatedAt) {
        return SyncPushAction.upload;
      }
      return local.contentKey == base.contentKey
          ? SyncPushAction.skipCloudNewer
          : SyncPushAction.skipDiverged;
    }
    if (cloud.contentKey == local.contentKey) return SyncPushAction.equal;
    final known = _usable(base);
    // Never synced here, and the cloud has something else: this device has
    // not seen that version, so it must pull before it may replace it.
    if (known == null) return SyncPushAction.skipNoBase;
    final cloudChanged = cloud.contentKey != known.contentKey;
    final localChanged = local.contentKey != known.contentKey;
    if (!cloudChanged) return SyncPushAction.upload;
    if (!localChanged) return SyncPushAction.skipCloudNewer;
    return SyncPushAction.skipDiverged;
  }

  /// What a push does with an entry this device deleted (a local tombstone).
  static SyncDeleteAction delete({
    required SyncManifestEntry? cloud,
    required SyncManifestEntry? base,
  }) {
    if (cloud == null || cloud.deleted) return SyncDeleteAction.nothing;
    final known = _usable(base);
    // Only a version this device synced may be deleted.
    if (known == null || cloud.contentKey != known.contentKey) {
      return SyncDeleteAction.keepCloud;
    }
    return SyncDeleteAction.deleteCloud;
  }

  /// Whether the uploaded manifest drops a cloud entry this device does not
  /// have at all. Only when this device synced that exact version and it is
  /// gone here since: the same outcome as before for local removals without
  /// a tombstone. Anything else (never seen here, or changed elsewhere since)
  /// stays listed for the devices that have it.
  static bool dropAbsent({
    required SyncManifestEntry cloud,
    required SyncManifestEntry? base,
  }) {
    if (cloud.deleted) return false;
    final known = _usable(base);
    return known != null && known.contentKey == cloud.contentKey;
  }

  static Set<String> protectedParents(
    SyncManifest local,
    SyncManifest cloud,
    SyncManifest previous,
    Map<String, String> characterBySession, {
    Set<String>? retainedKeys,
  }) {
    bool survives(SyncManifestEntry entry) {
      if (retainedKeys != null) return retainedKeys.contains(entry.key);
      final remote = cloud.entries[entry.key];
      // Empty trackers are synthesized for every chat. A missing child
      // with an unchanged base can follow the session cascade.
      if (remote == null) {
        return entry.type == 'chat' ||
            previous.entries[entry.key]?.contentKey != entry.contentKey;
      }
      return !remote.deleted ||
          pull(
                local: entry,
                cloud: remote,
                base: previous.entries[entry.key],
                localHoldsData: true,
              ) !=
              SyncPullAction.pull;
    }

    const children = {
      'memory_book',
      'tracker_snapshot',
      'tracker_value',
      'studio_config',
      'chat_summary',
      'memory_graph',
      'character_knowledge',
      'session_lorebook_overlays',
      'reconciliation_state',
    };
    final protected = <String>{
      for (final entry in local.entries.values)
        if (!entry.deleted && children.contains(entry.type) && survives(entry))
          entryKey('chat', entry.id),
    };
    for (final session in characterBySession.entries) {
      final key = entryKey('chat', session.key);
      final chat = local.entries[key];
      if (protected.contains(key) || chat == null || survives(chat)) {
        protected.add(entryKey('character', session.value));
      }
    }
    return protected;
  }

  /// What a pull does with a cloud entry.
  ///
  /// With a base the decision is three-way. Without one (never synced here)
  /// nothing tells which side is newer: timestamps cannot, so a local copy
  /// that holds data ([localHoldsData]) is never replaced unasked. Only an
  /// empty one (a fresh install's empty collections) takes the cloud copy.
  static SyncPullAction pull({
    required SyncManifestEntry? local,
    required SyncManifestEntry cloud,
    required SyncManifestEntry? base,
    required bool localHoldsData,
  }) {
    if (local == null) return SyncPullAction.pull;
    if (local.deleted) {
      if (cloud.deleted) return SyncPullAction.current;
      if (base == null || base.deleted) return SyncPullAction.pull;
      return cloud.contentKey == base.contentKey
          ? SyncPullAction.keepLocal
          : SyncPullAction.conflict;
    }
    if (base?.deleted == true &&
        cloud.deleted &&
        base!.updatedAt == cloud.updatedAt) {
      return SyncPullAction.keepLocal;
    }
    if (local.contentKey == cloud.contentKey && !cloud.deleted) {
      return SyncPullAction.current;
    }
    final known = _usable(base);
    if (known == null) {
      return localHoldsData ? SyncPullAction.conflict : SyncPullAction.pull;
    }
    final cloudChanged = cloud.deleted || cloud.contentKey != known.contentKey;
    final localChanged = local.contentKey != known.contentKey;
    if (!cloudChanged) return SyncPullAction.keepLocal;
    if (!localChanged) {
      // Only the cloud moved. Older builds recorded the local copy as the
      // base for unresolved conflicts and "keep local" choices, so such a
      // base can hide an edit never uploaded; its timestamp still says it is
      // newer than the cloud's. Ask rather than overwrite. This only ever
      // turns a pull into a conflict, never the reverse.
      return SyncConflictDetector.needsConflict(local, cloud)
          ? SyncPullAction.conflict
          : SyncPullAction.pull;
    }
    return SyncPullAction.conflict;
  }

  /// Push decision on scope hashes (see `FolderSyncScope`) for an entry the
  /// whole-payload decision would skip. Null when the base scope is unknown:
  /// the whole-payload decision stands.
  static SyncPushAction? pushScoped({
    required String local,
    required String cloud,
    required String? base,
  }) {
    // Only rows owned elsewhere differ; this device's copy holds them merged.
    if (local == cloud) return SyncPushAction.upload;
    if (base == null) return null;
    if (cloud == base) return SyncPushAction.upload;
    if (local == base) return SyncPushAction.skipCloudNewer;
    return SyncPushAction.skipDiverged;
  }

  /// Pull decision on scope hashes for an entry the whole-payload decision
  /// would apply or ask about. Null when the base scope is unknown.
  static SyncPullAction? pullScoped({
    required String local,
    required String cloud,
    required String? base,
  }) {
    if (local == cloud) return SyncPullAction.adoptCloudBase;
    if (base == null) return null;
    if (cloud == base) return SyncPullAction.keepLocal;
    if (local == base) return SyncPullAction.pull;
    return SyncPullAction.conflict;
  }

  static SyncManifestEntry? _usable(SyncManifestEntry? base) =>
      base == null || base.deleted ? null : base;
}

enum SyncPushAction {
  /// Upload: new here, or changed here while the cloud did not move.
  upload,

  /// Already the same in the cloud; nothing to upload.
  equal,

  /// The cloud moved and this device did not: a stale copy. Left for pull.
  skipCloudNewer,

  /// Both moved differently. Left alone; the next pull raises a conflict.
  skipDiverged,

  /// Never synced here and the cloud holds something else. Left for pull.
  skipNoBase;

  /// Not uploaded because the cloud holds a version this device has not
  /// pulled yet.
  bool get needsPull =>
      this == skipCloudNewer || this == skipDiverged || this == skipNoBase;
}

enum SyncDeleteAction { deleteCloud, keepCloud, nothing }

enum SyncPullAction {
  /// Local and cloud are the same.
  current,

  /// Apply the cloud copy.
  pull,

  /// Only this device changed it since the base: keep it for the next push.
  keepLocal,

  /// Both changed differently: ask the user.
  conflict,

  /// Nothing to apply (the scopes match), but the cloud version becomes the
  /// base, so the next push sends the rows that differ outside the scope.
  adoptCloudBase,
}

/// What a push did, for the sync sheet.
class SyncPushResult {
  /// Entries uploaded (or deleted in the cloud).
  final int uploaded;

  /// Entries left alone because the cloud has a newer or different version
  /// this device must pull first.
  final int needsPull;

  const SyncPushResult({this.uploaded = 0, this.needsPull = 0});
}

import '../../core/constants/build_channel.dart';

enum SyncProvider { dropbox, gdrive }

enum SyncStatus { idle, syncing, error, conflict }

enum EntityType {
  character,
  persona,
  chat,
  memoryBook,
  lorebooks,
  apiPresets,
  themePresets,
  themeState,
  localStorage,
  gallery,
  manifest,
}

class SyncManifestEntry {
  final String type;
  final String id;
  final String path;
  final int updatedAt;
  final String hash;
  final bool deleted;
  final String? charId;
  final String? imgId;
  final String? ext;

  /// For types that can hold a key: whether the file was written without
  /// keys. Null when the version that wrote it did not say, which means it
  /// may hold some.
  final bool? keyless;

  /// The device that uploaded `plugin_data`.
  final String? device;

  /// Hash of the content [hash] does not cover: the bytes of an avatar
  /// (`character`, `persona`) or the settings of a `memory_book`. Empty when
  /// there is none. Null for other types, and for a file a version before 18
  /// wrote, which did not say.
  ///
  /// [hash] stays what older versions compute, so a cloud folder shared with
  /// one of them compares the same on both sides.
  final String? detail;

  /// Hash of what merges instead of conflicting: the image ids of a
  /// character's gallery, or the links of the lorebooks. Empty when there are
  /// none, null as for [detail].
  final String? merged;

  const SyncManifestEntry({
    required this.type,
    required this.id,
    required this.path,
    required this.updatedAt,
    required this.hash,
    this.deleted = false,
    this.charId,
    this.imgId,
    this.ext,
    this.keyless,
    this.device,
    this.detail,
    this.merged,
  });

  String get key => entryKey(type, id);

  /// What decides whether two versions of this entry are the same. [merged]
  /// is left out: it never makes a conflict.
  String get contentKey => detail == null ? hash : '$hash+$detail';

  SyncManifestEntry withParts({required String? detail, String? merged}) =>
      SyncManifestEntry(
        type: type,
        id: id,
        path: path,
        updatedAt: updatedAt,
        hash: hash,
        deleted: deleted,
        charId: charId,
        imgId: imgId,
        ext: ext,
        keyless: keyless,
        device: device,
        detail: detail,
        merged: merged,
      );

  SyncManifestEntry copyWith({
    String? type,
    String? id,
    String? path,
    int? updatedAt,
    String? hash,
    bool? deleted,
    String? charId,
    String? imgId,
    String? ext,
  }) => SyncManifestEntry(
    type: type ?? this.type,
    id: id ?? this.id,
    path: path ?? this.path,
    updatedAt: updatedAt ?? this.updatedAt,
    hash: hash ?? this.hash,
    deleted: deleted ?? this.deleted,
    charId: charId ?? this.charId,
    imgId: imgId ?? this.imgId,
    ext: ext ?? this.ext,
    keyless: keyless,
    device: device,
    detail: detail,
    merged: merged,
  );

  /// This entry with [keyless] and [device] as given, null included.
  SyncManifestEntry marked(bool? keyless, {String? device}) =>
      SyncManifestEntry(
        type: type,
        id: id,
        path: path,
        updatedAt: updatedAt,
        hash: hash,
        deleted: deleted,
        charId: charId,
        imgId: imgId,
        ext: ext,
        keyless: keyless,
        device: device,
        detail: detail,
        merged: merged,
      );

  Map<String, dynamic> toJson() => {
    'type': type,
    'id': id,
    'path': path,
    'updatedAt': updatedAt,
    'hash': hash,
    'deleted': deleted,
    if (charId != null) 'charId': charId,
    if (imgId != null) 'imgId': imgId,
    if (ext != null) 'ext': ext,
    'keyless': ?keyless,
    'device': ?device,
    'detail': ?detail,
    'merged': ?merged,
  };

  factory SyncManifestEntry.fromJson(Map<String, dynamic> m) =>
      SyncManifestEntry(
        type: m['type'] as String,
        id: m['id'] as String,
        path: m['path'] as String,
        updatedAt: m['updatedAt'] as int,
        hash: m['hash'] as String,
        deleted: m['deleted'] as bool? ?? false,
        charId: m['charId'] as String?,
        imgId: m['imgId'] as String?,
        ext: m['ext'] as String?,
        keyless: m['keyless'] as bool?,
        device: m['device'] as String?,
        detail: m['detail'] as String?,
        merged: m['merged'] as String?,
      );
}

class SyncManifest {
  /// Bump when hash/canonicalization changes so push can skip re-uploading
  /// existing cloud files and refresh manifest only.
  ///
  /// Version history:
  ///   4 — baseline before pipeline_settings sync.
  ///   5 — added `pipeline_settings` entity type (per-session pipeline LLM
  ///         settings: cleaner/aux/consolidation config).
  ///   6 — removed `pipeline_settings` entity type. Pipeline settings are now
  ///         a singleton global in SharedPreferences, no longer synced as a
  ///         per-session Drift collection.
  ///   7 — added `tracker_value` entries for live `tracker_rows` / Tracker
  ///         Values, separate from rollback snapshots.
  ///   8 — added `studio_preset` entity type (DB-backed StudioPresetRows).
  ///   9 — added `local_storage` singleton for global PipelineSettings.
  ///  11 — added `character_knowledge` (atomic facts + session baseline).
  ///  12 — added merge-only `reconciliation_state` provenance.
  ///  13 — added immutable reconciliation effects to reconciliation state.
  ///  14 — added current session-local lorebook overlay projections.
  ///  15 — added the `plugins` singleton (installed plugins and their data).
  ///  16 — added the merge-only `usage_stats` singleton (time spent per
  ///         character and generations per model, one slot per device).
  ///  17 — `plugins` carries packages only; what plugins saved moved to
  ///         `plugin_data`, synced only with keys. Entries say whether they
  ///         were written without keys.
  ///  18 — avatar bytes, memory book settings, gallery images and lorebook
  ///         links are compared too, by hashes of their own in
  ///         `manifest_parts.json` (see `SyncManifestParts`).
  static const int currentVersion = 18;

  final int version;
  final String deviceId;
  final int? lastSync;
  final int createdAt;
  final Map<String, SyncManifestEntry> entries;

  /// Local canonical hashes recorded when a cloud payload was accepted.
  ///
  /// A pulled payload can normalize while being decoded or reconciled. The
  /// cloud hash remains the sync baseline, while this map identifies the
  /// unchanged local representation produced by that pull.
  final Map<String, String> acceptedLocalHashes;

  /// Whether the last cloud push included API/embedding keys in api_presets.
  final bool apiKeysIncluded;

  /// What only this device needs to know between two syncs: the galleries and
  /// lorebook links it last agreed on with the cloud, and cached image hashes.
  /// Kept with the manifest so it is reset with it, and never uploaded.
  final Map<String, dynamic> localState;

  const SyncManifest({
    this.version = 2,
    required this.deviceId,
    this.lastSync,
    required this.createdAt,
    this.entries = const {},
    this.acceptedLocalHashes = const {},
    this.apiKeysIncluded = false,
    this.localState = const {},
  });

  SyncManifest copyWith({
    int? version,
    String? deviceId,
    int? lastSync,
    int? createdAt,
    Map<String, SyncManifestEntry>? entries,
    Map<String, String>? acceptedLocalHashes,
    bool? apiKeysIncluded,
    Map<String, dynamic>? localState,
  }) => SyncManifest(
    version: version ?? this.version,
    deviceId: deviceId ?? this.deviceId,
    lastSync: lastSync ?? this.lastSync,
    createdAt: createdAt ?? this.createdAt,
    entries: entries ?? this.entries,
    acceptedLocalHashes: acceptedLocalHashes ?? this.acceptedLocalHashes,
    apiKeysIncluded: apiKeysIncluded ?? this.apiKeysIncluded,
    localState: localState ?? this.localState,
  );

  Map<String, dynamic> toJson({bool includeLocalState = true}) => {
    'version': version,
    'deviceId': deviceId,
    'lastSync': lastSync,
    'createdAt': createdAt,
    'apiKeysIncluded': apiKeysIncluded,
    // In the cloud the parts have a file of their own: older versions rewrite
    // the manifest without fields they do not know.
    'entries': entries.map(
      (k, v) => MapEntry(
        k,
        (includeLocalState ? v : v.withParts(detail: null)).toJson(),
      ),
    ),
    if (includeLocalState && acceptedLocalHashes.isNotEmpty)
      'acceptedLocalHashes': acceptedLocalHashes,
    if (includeLocalState && localState.isNotEmpty) 'localState': localState,
  };

  factory SyncManifest.fromJson(Map<String, dynamic> m) => SyncManifest(
    version: m['version'] as int? ?? 2,
    deviceId: m['deviceId'] as String? ?? '',
    lastSync: m['lastSync'] as int?,
    createdAt: m['createdAt'] as int? ?? DateTime.now().millisecondsSinceEpoch,
    apiKeysIncluded: m['apiKeysIncluded'] as bool? ?? false,
    entries: _parseEntries(m['entries'] as Map<String, dynamic>?),
    acceptedLocalHashes:
        (m['acceptedLocalHashes'] as Map<String, dynamic>?)?.map(
          (key, value) => MapEntry(key, value as String),
        ) ??
        const {},
    localState: m['localState'] as Map<String, dynamic>? ?? const {},
  );

  static Map<String, SyncManifestEntry> _parseEntries(Map<String, dynamic>? m) {
    if (m == null) return {};
    return m.map(
      (k, v) =>
          MapEntry(k, SyncManifestEntry.fromJson(v as Map<String, dynamic>)),
    );
  }
}

String entryKey(String type, String id) => '$type:$id';

/// Merge-only singleton with every device's usage counters (time spent, model
/// usage). Never conflicts and is never deleted: a pull folds the cloud copy
/// into the local one, and a push uploads the union.
const String usageStatsType = 'usage_stats';

/// Singleton with what the plugins saved. Listed, read and written only while
/// the user syncs keys.
const String pluginDataType = 'plugin_data';

/// Types whose payload can hold a key.
const keyBearingTypes = {
  'api_presets',
  'local_storage',
  'studio_config',
  'studio_preset',
  'theme_presets',
  'plugins',
  pluginDataType,
};

/// Merge-only singleton with theme folders, their memberships and deletion
/// tombstones. Never conflicts and is never deleted; see
/// `SyncThemeFolderStore`.
const String themeFoldersType = 'theme_folders';

/// The cloud file with [SyncManifestEntry.detail] and
/// [SyncManifestEntry.merged] of every entry that has them.
const String manifestPartsType = 'manifest_parts';

/// Name of the Glaze root folder in the cloud provider.
///
/// Reuses [legacyDataFolderName], the desktop data folder's name before the
/// Gokko rename: `Glaze-R` on stable, `Glaze-R-nightly` on nightly. It stays
/// that so existing cloud trees keep syncing. Keeping
/// the channels apart matters as soon as two of them are
/// installed side by side and pointed at the same cloud account — otherwise
/// they overwrite each other's entities through a shared manifest.
const String cloudRootFolderName = legacyDataFolderName;

/// Root of the Glaze tree in the cloud provider, as an absolute path.
///
/// Every cloud path in the sync layer is built from this, so the channel split
/// is a single-constant change for Google Drive. Dropbox needs one extra step
/// — see `_channelSubfolder` in `dropbox_adapter.dart`.
const String cloudBase = '/$cloudRootFolderName';

const int maxSyncPayloadBytes = 30 * 1024 * 1024;

String cloudPath(String type, String id) {
  switch (type) {
    case 'character':
      return '$cloudBase/characters/$id.json';
    case 'persona':
      return '$cloudBase/personas/$id.json';
    case 'chat':
      return '$cloudBase/chats/$id.json';
    case 'memory_book':
      return '$cloudBase/memory_books/$id.json';
    case 'extension_preset':
      return '$cloudBase/extension_presets/$id.json';
    case 'extensions_settings':
      return '$cloudBase/extensions_settings.json';
    case 'info_block':
      return '$cloudBase/info_blocks/$id.json';
    case 'tracker_snapshot':
      return '$cloudBase/tracker_snapshots/$id.json';
    case 'tracker_value':
      return '$cloudBase/tracker_values/$id.json';
    case 'studio_config':
      return '$cloudBase/studio_configs/$id.json';
    case 'studio_preset':
      return '$cloudBase/studio_presets/$id.json';
    case 'chat_summary':
      return '$cloudBase/chat_summaries/$id.json';
    case 'character_folders':
      return '$cloudBase/character_folders.json';
    case 'folders':
      return '$cloudBase/folders.json';
    case 'memory_graph':
      return '$cloudBase/memory_graphs/$id.json';
    case 'character_knowledge':
      return '$cloudBase/character_knowledge/$id.json';
    case 'session_lorebook_overlays':
      return '$cloudBase/session_lorebook_overlays/$id.json';
    case 'reconciliation_state':
      return '$cloudBase/reconciliation_state/$id.json';
    case 'lorebooks':
      return '$cloudBase/lorebooks.json';
    case 'api_presets':
      return '$cloudBase/api_presets.json';
    case 'theme_presets':
      return '$cloudBase/theme_presets.json';
    case 'ui_themes':
      return '$cloudBase/ui_themes.json';
    case 'theme_state':
      return '$cloudBase/theme_state.json';
    case 'local_storage':
      return '$cloudBase/local_storage.json';
    case 'plugins':
      return '$cloudBase/plugins.json';
    case pluginDataType:
      return '$cloudBase/plugin_data.json';
    case usageStatsType:
      return '$cloudBase/usage_stats.json';
    case themeFoldersType:
      return '$cloudBase/theme_folders.json';
    case 'manifest':
      return '$cloudBase/manifest.json';
    case manifestPartsType:
      return '$cloudBase/manifest_parts.json';
    default:
      return '$cloudBase/misc/$id.json';
  }
}

/// Canonical path for comparing manifest entry paths with cloud list_folder results.
/// Dropbox app-folder listings omit the [cloudBase] prefix; GDrive uses full
/// paths. (`DropboxAdapter` strips its own channel sub-folder before returning
/// listings, so both providers reach this function Glaze-root-relative.)
String normalizeCloudSyncPath(String path) {
  var p = path.trim();
  if (p.isEmpty) return p;
  if (p.startsWith('$cloudBase/')) {
    p = p.substring(cloudBase.length);
  } else if (p == cloudBase) {
    p = '/';
  }
  if (!p.startsWith('/')) p = '/$p';
  return p;
}

bool cloudSyncPathExists(Set<String> normalizedPaths, String entryPath) {
  return normalizedPaths.contains(normalizeCloudSyncPath(entryPath));
}

String galleryCloudPath(String charId, String imgId, String ext) =>
    '$cloudBase/gallery/$charId/$imgId.$ext';

String personaAvatarCloudPath(String personaId, String ext) =>
    '$cloudBase/persona_avatars/$personaId/avatar.$ext';

/// Package of one installed plugin. The plugins themselves travel
/// as the single `plugins` entry, so their files are keyed by plugin id here.
String pluginFilesCloudPath(String pluginId) =>
    '$cloudBase/plugins/$pluginId.zip';

/// What one installed plugin saved; see [pluginDataType].
String pluginDataCloudPath(String pluginId) =>
    '$cloudBase/plugin_data/$pluginId.zip';

/// Cover image of an LLM preset. Presets themselves travel as the single
/// `theme_presets` entry, so their binaries are keyed by preset id here.
String presetImageCloudPath(String presetId, String ext) =>
    '$cloudBase/preset_images/$presetId/cover.$ext';

import 'dart:typed_data';

import '../models/api_config.dart';
import '../models/character.dart';
import '../models/chat_message.dart';
import '../models/lorebook.dart';
import '../models/memory_book.dart';
import '../models/persona.dart';
import '../models/preset.dart';
import '../models/studio_config.dart';

abstract class SyncCharacterStore {
  Future<List<Character>> getAll();
  Future<Character?> getById(String id);
  Future<void> put(Character c);
  Future<void> delete(String id);
}

abstract class SyncChatStore {
  Future<List<SessionMetadata>> getAllSessionMetadata();
  Future<ChatSession?> getById(String id);
  Future<void> put(ChatSession s);

  /// Changes the stored chat in one transaction. Null when there is none, or
  /// [mutate] returned null.
  Future<ChatSession?> mutateSession({
    required String sessionId,
    required ChatSession? Function(ChatSession session) mutate,
  });
  Future<void> delete(String id);
}

abstract class SyncPersonaStore {
  Future<List<Persona>> getAll();
  Future<Persona?> getById(String id);
  Future<void> put(Persona p);
  Future<void> delete(String id);
}

abstract class SyncPresetStore {
  Future<List<Preset>> getAll();
  Future<Preset?> getById(String id);
  Future<void> put(Preset p);
  Future<void> delete(String id);
}

abstract class SyncApiConfigStore {
  Future<List<ApiConfig>> getAll();
  Future<ApiConfig?> getById(String id);
  Future<void> put(ApiConfig c);
  Future<void> delete(String id);
}

abstract class SyncLorebookStore {
  Future<List<Lorebook>> getAll();
  Future<Lorebook?> getById(String id);
  Future<void> put(Lorebook l);

  /// [keepUnreadable] keeps the stored entries this build cannot read; false
  /// when [lorebooks] are complete copies that replace the stored ones.
  Future<void> putAll(List<Lorebook> lorebooks, {bool keepUnreadable = true});
  Future<void> delete(String id);
}

abstract class SyncMemoryBookStore {
  Future<List<MemoryBook>> getAll();
  Future<MemoryBook?> getBySessionId(String sessionId);
  Future<void> put(MemoryBook book);
  Future<void> deleteBySessionId(String sessionId);
}

abstract class SyncEmbeddingStore {
  Future<void> deleteBySourceId(String sourceId);
}

abstract class SyncImageStore {
  String? absolutePath(String? relativePath);
  Future<String> saveBytes(
    Uint8List bytes,
    String subfolder,
    String filename,
    String ext,
  );
}

abstract class SyncTrackerSnapshotStore {
  Future<List<String>> getAllSessionIds();
  Future<List<Map<String, dynamic>>> getBySessionId(String sessionId);
  Future<void> deleteBySessionId(String sessionId);

  /// Replaces everything of [sessionId] with [rows], all of it or nothing.
  Future<void> applyBySessionId(
    String sessionId,
    List<Map<String, dynamic>> rows,
  );
}

abstract class SyncTrackerValueStore {
  Future<List<String>> getAllSessionIds();
  Future<List<Map<String, dynamic>>> getBySessionId(String sessionId);
  Future<void> deleteBySessionId(String sessionId);

  /// Replaces everything of [sessionId] with [rows], all of it or nothing.
  Future<void> applyBySessionId(
    String sessionId,
    List<Map<String, dynamic>> rows,
  );
}

abstract class SyncStudioConfigStore {
  Future<List<StudioConfig>> getAll();
  Future<StudioConfig?> getById(String id);
  Future<void> put(StudioConfig config);
  Future<void> delete(String id);
}

abstract class SyncStudioPresetStore {
  Future<List<StudioPreset>> getAll();
  Future<StudioPreset?> getById(String id);
  Future<void> put(StudioPreset preset);
  Future<void> delete(String id);

  /// The stored parts this build cannot read, by the names in
  /// `StudioPresetParts`. Null when one is not even JSON, so there is no
  /// telling what it held.
  Future<Map<String, Object?>?> unreadableParts(String id);

  /// [put], with [parts] stored where [preset] has blanks for them.
  Future<void> putWithParts(StudioPreset preset, Map<String, Object?> parts);
}

abstract class SyncChatSummaryStore {
  Future<List<String>> getAllSessionIds();
  Future<Map<String, dynamic>?> getBySessionId(String sessionId);
  Future<void> putRaw(Map<String, dynamic> summary);
  Future<void> deleteBySessionId(String sessionId);
}

abstract class SyncCharacterFolderStore {
  Future<Map<String, dynamic>> getAll();
  Future<void> applyAll(Map<String, dynamic> data);
}

/// Generic folders for the non-legacy list domains (lorebooks, personas, image
/// styles, regex) plus chat/Studio preset folders, synced as one singleton
/// payload. Character folders travel in their own [SyncCharacterFolderStore].
///
/// Each collection is replaced wholesale on apply — folders are small,
/// last-write-wins state with no merge semantics worth inventing.
abstract class SyncFolderStore {
  Future<Map<String, dynamic>> getAll();
  Future<void> applyAll(Map<String, dynamic> data);
}

/// Theme folders, synced as the merge-only `theme_folders` singleton.
///
/// Builds before theme folders existed rewrite the generic `folders` payload
/// and drop unknown manifest entries, so theme folders cannot be replaced
/// wholesale: every sync folds the cloud copy into the local one, item by item,
/// and uploads the union.
abstract class SyncThemeFolderStore {
  /// The local state with versions and deletion tombstones.
  Future<Map<String, dynamic>> payload();

  /// Folds [cloud] (the `theme_folders` file) and [foldersMirror] (theme rows
  /// found in the generic `folders` payload) into the local folders.
  Future<void> merge({
    Map<String, dynamic>? cloud,
    Map<String, dynamic>? foldersMirror,
  });

  /// Which folder rows belong to theme folder sync, so the generic folder
  /// sync leaves exactly those alone.
  Future<ThemeFolderOwnership> ownership();
}

/// The one ownership rule both folder adapters follow.
///
/// Theme rows belong to theme folder sync. So does a lorebook row with the ID
/// of a known theme folder ([themeFolderIds]): that is what a build without
/// theme folders makes of one. But only when the lorebook inventory is known
/// ([lorebookIds]) and none of the row's members is a lorebook: otherwise it
/// may be a real lorebook folder, and it is left as it is. Rows of every
/// other domain (persona, image style, regex, unknown) never belong to theme
/// folder sync, whatever their ID.
class ThemeFolderOwnership {
  static const themeDomain = 'theme';
  static const lorebookDomain = 'lorebook';

  /// Every theme folder ID this device knows, deleted ones included.
  final Set<String> themeFolderIds;

  /// Lorebook IDs, or null when they could not be looked up.
  final Set<String>? lorebookIds;

  const ThemeFolderOwnership(this.themeFolderIds, this.lorebookIds);

  bool owns(String folderId, String domain, Iterable<String> memberIds) {
    if (domain == themeDomain) return true;
    if (domain != lorebookDomain) return false;
    if (!themeFolderIds.contains(folderId)) return false;
    final lorebooks = lorebookIds;
    if (lorebooks == null) return false;
    return !memberIds.any(lorebooks.contains);
  }
}

/// Theme folder sync stopped instead of guessing. The message says why and
/// what to do; the next sync can go ahead.
class ThemeFolderSyncStateException implements Exception {
  final String message;
  ThemeFolderSyncStateException(this.message);

  @override
  String toString() => 'Theme folder sync: $message';
}

/// The cloud theme folders file was written by a newer version of the app in
/// a format this build cannot read. The file is left as it is; updating the
/// app on this device lets theme folders sync again.
class ThemeFolderUpdateRequiredException extends ThemeFolderSyncStateException {
  ThemeFolderUpdateRequiredException()
    : super(
        'Theme folders in the cloud were saved by a newer version of Gokko. '
        'They were left as they are, and folder changes from this device wait '
        'until you update the app here. Everything else was synced.',
      );
}

abstract class SyncMemoryGraphStore {
  Future<List<String>> getAllSessionIds();
  Future<Map<String, dynamic>?> getBySessionId(String sessionId);
  Future<void> applyBySessionId(String sessionId, Map<String, dynamic> data);
  Future<void> deleteBySessionId(String sessionId);
}

/// Provenance-preserving atomic character facts plus the immutable baseline
/// selected for a chat session. The collection is synced as one payload so a
/// pulled session never gets facts without its source-card evidence.
abstract class SyncCharacterKnowledgeStore {
  Future<List<String>> getAllSessionIds();
  Future<Map<String, dynamic>?> getBySessionId(String sessionId);
  Future<void> applyBySessionId(String sessionId, Map<String, dynamic> data);
  Future<void> deleteBySessionId(String sessionId);
}

/// Current session-local lorebook projection. Immutable rewrite provenance is
/// intentionally local unless its complete canon graph can be synchronized.
abstract class SyncSessionLorebookOverlayStore {
  Future<List<String>> getAllSessionIds();
  Future<Map<String, dynamic>?> getBySessionId(String sessionId);
  Future<void> applyBySessionId(String sessionId, Map<String, dynamic> data);
  Future<void> deleteBySessionId(String sessionId);
}

/// Merge-only reconciliation and Card Evolution provenance for one session.
/// Implementations must never replace a longer immutable chain with a stale
/// device's shorter copy.
abstract class SyncReconciliationStateStore {
  Future<List<String>> getAllSessionIds();
  Future<Map<String, dynamic>?> getBySessionId(String sessionId);
  Future<Map<String, dynamic>> mergeBySessionId(
    String sessionId,
    Map<String, dynamic> data,
  );
  Future<void> deleteBySessionId(String sessionId);
}
